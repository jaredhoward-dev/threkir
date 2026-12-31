import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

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
  final ImportFailureLog unreadableMaps = newImportFailureLog();
  int alreadyHere = 0;
  int photos = 0;
  int batches = 0;
}

Future<WholeArchive> readWholeArchive(
  File zip, {
  int startRow = 0,
  Set<String> knownIds = const {},
  List<TimedEffort> efforts = const [],
  List<TimedEffort> stravaEfforts = const [],
}) async {
  final archive = await StravaArchive.open(zip,
      startRow: startRow,
      knownIds: knownIds,
      efforts: efforts,
      stravaEfforts: stravaEfforts);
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
      out.unreadableMaps.items.addAll(batch.unreadableMaps);
      out.alreadyHere += batch.alreadyHere;
      out.photos += batch.photos;
    }
  } finally {
    await archive.close();
  }
}

/// The header of an English `activities.csv` as Strava writes it today, the
/// same line as `FULL_HEADER` in
/// apps/web/src/lib/integrations/strava_archive_import.test.ts.
const fullStravaHeader =
    'Activity ID,Activity Date,Activity Name,Activity Type,Activity Description,Elapsed Time,Distance,Max Heart Rate,Relative Effort,Commute,Activity Private Note,Activity Gear,Filename,Athlete Weight,Bike Weight,Elapsed Time,Moving Time,Distance,Max Speed,Average Speed,Elevation Gain,Elevation Loss,Elevation Low,Elevation High,Max Grade,Average Grade,Average Positive Grade,Average Negative Grade,Max Cadence,Average Cadence,Max Heart Rate,Average Heart Rate,Max Watts,Average Watts,Calories,Max Temperature,Average Temperature,Relative Effort,Total Work,Number of Runs,Uphill Time,Downhill Time,Other Time,Perceived Exertion,Type,Start Time,Weighted Average Power,Power Count,Prefer Perceived Exertion,Perceived Relative Effort,Commute,Total Weight Lifted,From Upload,Grade Adjusted Distance,Weather Observation Time,Weather Condition,Weather Temperature,Apparent Temperature,Dewpoint,Humidity,Weather Pressure,Wind Speed,Wind Gust,Wind Bearing,Precipitation Intensity,Sunrise Time,Sunset Time,Moon Phase,Bike,Gear,Precipitation Probability,Precipitation Type,Cloud Cover,Weather Visibility,UV Index,Weather Ozone,Jump Count,Total Grit,Average Flow,Flagged,Average Elapsed Speed,Dirt Distance,Newly Explored Distance,Newly Explored Dirt Distance,Activity Count,Total Steps,Carbon Saved,Pool Length,Training Load,Intensity,Average Grade Adjusted Pace,Timer Time,Total Cycles,Recovery,With Pet,Competition,Long Run,For a Cause,Media';

final int fullStravaWidth = fullStravaHeader.split(',').length;

/// The same columns under names in a language the reader has no names for.
final String spanishStravaHeader = [
  'ID de actividad,Fecha de la actividad,Nombre de la actividad,Tipo de actividad,Descripción de la actividad,Tiempo transcurrido,Distancia,Ritmo cardiaco máx.,Esfuerzo Relativo,Desplazamiento,Nota privada de la actividad,Equipamiento de la actividad,Nombre del archivo,Peso del deportista,Peso de la bicicleta,Tiempo transcurrido,Tiempo en movimiento,Distancia,Velocidad máx.,Velocidad promedio,Desnivel positivo,Desnivel negativo,Altura mínima,Altura máxima,Pendiente máx.,Pendiente promedio,Pendiente positiva promedio,Pendiente negativa promedio,Cadencia máx.,Cadencia promedio,Ritmo cardiaco máx.,Ritmo cardiaco promedio',
  for (var i = 33; i < fullStravaWidth; i++) 'Columna $i',
  'Multimedia',
].join(',');

/// One row of a full-width `activities.csv`. [shown] is the first block's
/// distance, in the account's own unit and decimals.
class FullStravaRow {
  const FullStravaRow({
    required this.id,
    required this.date,
    required this.name,
    this.type = 'Run',
    this.description = '',
    this.privateNote = '',
    this.gear = '',
    this.file = '',
    this.elapsedS,
    this.movingS = 1800,
    this.metres = 5000,
    this.shown,
    this.gainM,
    this.cadence,
    this.maxHr,
    this.avgHr,
    this.media = '',
  });

  final String id;
  final String date;
  final String name;
  final String type;
  final String description;
  final String privateNote;
  final String gear;
  final String file;
  final int? elapsedS;
  final int movingS;
  final double metres;
  final String? shown;
  final double? gainM;
  final double? cadence;
  final double? maxHr;
  final double? avgHr;
  final String media;
}

/// A full-width `activities.csv`: a byte-order mark, CRLF line ends and a
/// trailing blank line, as Strava's own file has.
String fullStravaCsv(List<FullStravaRow> rows, {String? header}) {
  String q(String s) => '"${s.replaceAll('"', '""')}"';
  String n(double? v) => v == null ? '' : v.toStringAsFixed(1);
  final lines = [
    for (final r in rows)
      () {
        final cells = List.filled(fullStravaWidth, '');
        final elapsed = r.elapsedS ?? r.movingS + 100;
        cells[0] = r.id;
        cells[1] = q(r.date);
        cells[2] = q(r.name);
        cells[3] = r.type;
        cells[4] = q(r.description);
        cells[5] = '$elapsed';
        cells[6] = q(r.shown ?? (r.metres / 1000).toStringAsFixed(2));
        cells[7] = n(r.maxHr);
        cells[9] = 'false';
        cells[10] = q(r.privateNote);
        cells[11] = q(r.gear);
        cells[12] = r.file;
        cells[15] = n(elapsed.toDouble());
        cells[16] = n(r.movingS.toDouble());
        cells[17] = n(r.metres);
        cells[20] = n(r.gainM);
        cells[29] = n(r.cadence);
        cells[30] = n(r.maxHr);
        cells[31] = n(r.avgHr);
        cells[fullStravaWidth - 1] = q(r.media);
        return cells.join(',');
      }(),
  ];
  return ['\ufeff${header ?? fullStravaHeader}', ...lines, ''].join('\r\n');
}

/// A FIT recorded outdoors: five positions a second apart with the watch's
/// own distance and heart rate, and a generic running session unless
/// [session] is false (a watch that died before it wrote one). The same bytes
/// as `gpsFit` in the web test named above. Without [stream] no record has a
/// distance. It starts at [at].
Uint8List gpsFit({
  bool session = true,
  int points = 5,
  bool stream = true,
  int sessionMetres = 44,
  DateTime? at,
}) {
  List<int> u32(int v) =>
      [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
  int semicircles(double deg) => (deg * 2147483648 / 180).round();
  final body = <int>[];
  void define(int local, int global, List<List<int>> fields) => body.addAll([
        0x40 | local, 0, 0, global & 0xFF, global >> 8, fields.length,
        for (final f in fields) ...f,
      ]);
  // Seconds from the FIT epoch, 31 December 1989.
  final t0 = at == null
      ? 1000000000
      : at.difference(DateTime.utc(1989, 12, 31)).inSeconds;
  define(0, 20, [
    [253, 4, 0x86],
    [0, 4, 0x85],
    [1, 4, 0x85],
    [5, 4, 0x86],
    [3, 1, 0x02],
  ]);
  for (var i = 0; i < points; i++) {
    body.addAll([
      0,
      ...u32(t0 + i),
      ...u32(semicircles(51.5 + i * 0.0001)),
      ...u32(semicircles(-0.1278)),
      ...u32(stream ? i * 1100 : 0xFFFFFFFF),
      140 + i,
    ]);
  }
  if (session) {
    define(1, 18, [
      [2, 4, 0x86],
      [5, 1, 0x00],
      [6, 1, 0x00],
      [7, 4, 0x86],
      [9, 4, 0x86],
    ]);
    body.addAll([1, ...u32(t0), 1, 0, ...u32(4 * 1000), ...u32(sessionMetres * 100)]);
  }
  return Uint8List.fromList([
    12, 0x10, 2140 & 0xFF, 2140 >> 8, ...u32(body.length), ...'.FIT'.codeUnits,
    ...body, 0, 0,
  ]);
}

/// A zip of [files] at [path], `activities.csv` among them. Every member is
/// under [folder] when one is given, and its name is written with [separator]
/// between folders: `\` is what some Windows tools write.
File writeStravaZip(
  String path,
  Map<String, List<int>> files, {
  String folder = '',
  String separator = '/',
}) {
  final archive = Archive();
  files.forEach((name, bytes) => archive.addFile(ArchiveFile(
      '$folder$name'.replaceAll('/', separator), bytes.length, bytes)));
  return File(path)..writeAsBytesSync(ZipEncoder().encode(archive));
}
