/// Reads `activities.csv` from a Strava archive, whatever language the account
/// uses: Strava writes the column names, the dates and the first block's
/// decimals in the account's language.
///
/// Columns are found by name in English, German and French, the three headers
/// seen in real exports. Those three put the same column at the same position
/// up to `Average Heart Rate`, so any other language is read by position, once
/// the rows under the header look like Strava's.
///
/// The second ("raw") block repeats elapsed time and distance in seconds and
/// metres. The first block's distance is in the athlete's own unit, so it is
/// the fallback.
///
/// TS↔Dart parity pair with
/// `apps/web/src/lib/integrations/strava_export_csv.ts`, held to
/// `fixtures/strava_export_cases.json` (decisions § 3019).
library;

enum StravaExportColumn {
  id,
  date,
  name,
  type,
  description,
  elapsed,
  distance,
  privateNote,
  gear,
  filename,
  elapsedRaw,
  moving,
  distanceRaw,
  elevationGain,
  averageCadence,
  maxHeartRate,
  averageHeartRate,
  media,
}

class StravaExportLayout {
  final Map<StravaExportColumn, int> columns;

  /// A bare comma in a number is a decimal point, as in "4,97".
  final bool decimalComma;

  /// What multiplies the first block's distance into metres.
  final double distanceUnitM;

  const StravaExportLayout({
    required this.columns,
    required this.decimalComma,
    required this.distanceUnitM,
  });
}

/// [layout] is null when the file lacks the columns in [missing], named as an
/// English export spells them.
class StravaExportHeader {
  final StravaExportLayout? layout;
  final List<String> missing;

  const StravaExportHeader.read(StravaExportLayout this.layout)
      : missing = const [];
  const StravaExportHeader.lacking(this.missing) : layout = null;
}

/// One row, with every number in SI units. A cell that is empty or unreadable
/// is null, so a caller can tell "0" from "not said".
class StravaExportRow {
  final String id;

  /// In UTC, or null when the cell is not a date this reads.
  final DateTime? startedAt;
  final String rawDate;
  final String name;
  final String type;
  final String description;
  final String privateNote;
  final String gear;
  final String filename;
  final String media;

  /// Moving time, or elapsed time when the row has none.
  final double? durationS;
  final double? elapsedS;
  final double? distanceM;
  final double? elevationGainM;
  final double? averageCadence;
  final double? averageHeartRate;
  final double? maxHeartRate;

  const StravaExportRow({
    required this.id,
    required this.startedAt,
    required this.rawDate,
    required this.name,
    required this.type,
    required this.description,
    required this.privateNote,
    required this.gear,
    required this.filename,
    required this.media,
    required this.durationS,
    required this.elapsedS,
    required this.distanceM,
    required this.elevationGainM,
    required this.averageCadence,
    required this.averageHeartRate,
    required this.maxHeartRate,
  });
}

const Map<StravaExportColumn, int> _positions = {
  StravaExportColumn.id: 0,
  StravaExportColumn.date: 1,
  StravaExportColumn.name: 2,
  StravaExportColumn.type: 3,
  StravaExportColumn.description: 4,
  StravaExportColumn.elapsed: 5,
  StravaExportColumn.distance: 6,
  StravaExportColumn.privateNote: 10,
  StravaExportColumn.gear: 11,
  StravaExportColumn.filename: 12,
  StravaExportColumn.elapsedRaw: 15,
  StravaExportColumn.moving: 16,
  StravaExportColumn.distanceRaw: 17,
  StravaExportColumn.elevationGain: 20,
  StravaExportColumn.averageCadence: 29,
  StravaExportColumn.maxHeartRate: 30,
  StravaExportColumn.averageHeartRate: 31,
};

/// The photo column is last, and the columns before it grow with each export
/// era. An archive old enough to have none is shorter than this.
const int _mediaMinColumns = 80;

/// Columns a name can appear twice for take the second one as the raw block.
const Map<StravaExportColumn, List<String>> _columnNames = {
  StravaExportColumn.id: ['activity id', 'aktivitäts-id', "id de l'activité"],
  StravaExportColumn.date: [
    'activity date',
    'aktivitätsdatum',
    "date de l'activité",
  ],
  StravaExportColumn.name: [
    'activity name',
    'name der aktivität',
    "nom de l'activité",
  ],
  StravaExportColumn.type: [
    'activity type',
    'sport type',
    'aktivitätsart',
    "type d'activité",
  ],
  StravaExportColumn.description: [
    'activity description',
    'aktivitätsbeschreibung',
    "description de l'activité",
  ],
  StravaExportColumn.elapsed: [
    'elapsed time',
    'verstrichene zeit',
    'temps écoulé',
  ],
  StravaExportColumn.distance: ['distance', 'distanz'],
  StravaExportColumn.privateNote: [
    'activity private note',
    'hinweis zur privatsphäre für aktivitäten',
    'note privée sur les activités',
  ],
  StravaExportColumn.gear: [
    'activity gear',
    'aktivitätsausrüstung',
    "matériel utilisé pour l'activité",
  ],
  StravaExportColumn.filename: ['filename', 'dateiname', 'nom du fichier'],
  StravaExportColumn.moving: [
    'moving time',
    'moving time (seconds)',
    'bewegungszeit',
    'durée de déplacement',
  ],
  StravaExportColumn.elevationGain: [
    'elevation gain',
    'elevation gain (m)',
    'höhenzunahme',
    'dénivelé positif',
  ],
  StravaExportColumn.averageCadence: [
    'average cadence',
    'durchschnittliche trittfrequenz',
    'cadence moyenne',
  ],
  StravaExportColumn.averageHeartRate: [
    'average heart rate',
    'durchschnittliche herzfrequenz',
    'fréquence cardiaque moyenne',
  ],
  StravaExportColumn.maxHeartRate: [
    'max heart rate',
    'max. herzfrequenz',
    'fréquence cardiaque max.',
  ],
  StravaExportColumn.media: ['media', 'medien', 'support'],
};

const _distanceMNames = [
  'distance (m)',
  'distance in meters',
  'distance in metres',
];
const _distanceKmNames = [
  'distance (km)',
  'distance in kilometers',
  'distance in kilometres',
];
const _distanceMiNames = ['distance (mi)', 'distance in miles'];
const double _metresPerMile = 1609.344;

String _cleanHeader(String cell) =>
    cell.replaceFirst('\ufeff', '').replaceAll('’', "'").trim().toLowerCase();

/// Where each column is, or the required ones the file does not have. [rows]
/// are some of the rows under the header: only a header in a language with no
/// names here needs them.
StravaExportHeader readStravaExportHeader(
  List<String> header,
  List<List<String>> rows,
) {
  final names = header.map(_cleanHeader).toList();
  List<int> all(List<String> wanted) => [
        for (var i = 0; i < names.length; i++)
          if (wanted.contains(names[i])) i,
      ];

  final columns = <StravaExportColumn, int>{};
  for (final MapEntry(:key, value: wanted) in _columnNames.entries) {
    final found = all(wanted);
    if (found.isEmpty) continue;
    if (key == StravaExportColumn.type) {
      // "Activity Type" wins over "Sport Type" wherever either sits.
      columns[key] =
          wanted.map(names.indexOf).firstWhere((i) => i >= 0);
    } else if (key == StravaExportColumn.maxHeartRate) {
      columns[key] = found.last;
    } else {
      columns[key] = found.first;
    }
    if (found.length > 1) {
      if (key == StravaExportColumn.elapsed) {
        columns[StravaExportColumn.elapsedRaw] = found[1];
      }
      if (key == StravaExportColumn.distance) {
        columns[StravaExportColumn.distanceRaw] = found[1];
      }
    }
  }
  var distanceUnitM = 1000.0;
  if (!columns.containsKey(StravaExportColumn.distance)) {
    final metres = all(_distanceMNames).firstOrNull;
    final km = all(_distanceKmNames).firstOrNull;
    final miles = all(_distanceMiNames).firstOrNull;
    if (metres != null) columns[StravaExportColumn.distanceRaw] = metres;
    if (km != null) {
      columns[StravaExportColumn.distance] = km;
    } else if (miles != null) {
      columns[StravaExportColumn.distance] = miles;
      distanceUnitM = _metresPerMile;
    }
  }

  final missing = _missingColumns(columns);
  final idAt = columns[StravaExportColumn.id];
  if (missing.isEmpty) {
    return StravaExportHeader.read(StravaExportLayout(
      columns: columns,
      decimalComma: names[idAt!] != 'activity id',
      distanceUnitM: distanceUnitM,
    ));
  }
  // A header naming the id column is in a language read above, so what it
  // lacks is lacking. Guessing by position there would put another column's
  // numbers in its place.
  if (idAt == null && _looksLikeStravaLayout(header, rows)) {
    return StravaExportHeader.read(StravaExportLayout(
      columns: {
        for (final MapEntry(:key, value: at) in _positions.entries)
          if (at < header.length) key: at,
        if (header.length >= _mediaMinColumns)
          StravaExportColumn.media: header.length - 1,
      },
      decimalComma: true,
      distanceUnitM: 1000,
    ));
  }
  return StravaExportHeader.lacking(missing);
}

List<String> _missingColumns(Map<StravaExportColumn, int> columns) {
  bool lacks(StravaExportColumn c) => !columns.containsKey(c);
  return [
    if (lacks(StravaExportColumn.id)) 'Activity ID',
    if (lacks(StravaExportColumn.date)) 'Activity Date',
    if (lacks(StravaExportColumn.type)) 'Activity Type',
    if (lacks(StravaExportColumn.filename)) 'Filename',
    if (lacks(StravaExportColumn.moving) && lacks(StravaExportColumn.elapsed))
      'Moving Time',
    if (lacks(StravaExportColumn.distance) &&
        lacks(StravaExportColumn.distanceRaw))
      'Distance',
  ];
}

final _digits = RegExp(r'^\d+$');
final _plainNumberOrBlank = RegExp(r'^(\d+(\.\d+)?)?$');

bool _looksLikeStravaLayout(List<String> header, List<List<String>> rows) {
  final lastRaw = _positions[StravaExportColumn.distanceRaw]!;
  if (header.length <= lastRaw) return false;
  final sample = rows.where((r) => r.length > lastRaw).take(20).toList();
  if (sample.isEmpty) return false;
  return sample.every((r) {
    final file = r[_positions[StravaExportColumn.filename]!].trim();
    return _digits.hasMatch(r[_positions[StravaExportColumn.id]!].trim()) &&
        (file.isEmpty || file.startsWith('activities/')) &&
        const [
          StravaExportColumn.elapsedRaw,
          StravaExportColumn.moving,
          StravaExportColumn.distanceRaw,
        ].every((c) => _plainNumberOrBlank.hasMatch(r[_positions[c]!].trim()));
  });
}

StravaExportRow readStravaExportRow(
  List<String> row,
  StravaExportLayout layout,
) {
  String text(StravaExportColumn key) {
    final at = layout.columns[key];
    return at == null || at >= row.length ? '' : row[at].trim();
  }

  double? number(StravaExportColumn key) =>
      parseStravaNumber(text(key), decimalComma: layout.decimalComma);
  double? positive(double? value) => value != null && value > 0 ? value : null;

  final elapsedS = positive(number(StravaExportColumn.elapsedRaw)) ??
      positive(number(StravaExportColumn.elapsed));
  final shown = number(StravaExportColumn.distance);
  return StravaExportRow(
    id: text(StravaExportColumn.id),
    startedAt: parseStravaExportDate(text(StravaExportColumn.date)),
    rawDate: text(StravaExportColumn.date),
    name: text(StravaExportColumn.name),
    type: text(StravaExportColumn.type),
    description: text(StravaExportColumn.description),
    privateNote: text(StravaExportColumn.privateNote),
    gear: text(StravaExportColumn.gear),
    filename: text(StravaExportColumn.filename),
    media: text(StravaExportColumn.media),
    durationS: positive(number(StravaExportColumn.moving)) ?? elapsedS,
    elapsedS: elapsedS,
    distanceM: number(StravaExportColumn.distanceRaw) ??
        (shown == null ? null : shown * layout.distanceUnitM),
    elevationGainM: number(StravaExportColumn.elevationGain),
    averageCadence: positive(number(StravaExportColumn.averageCadence)),
    averageHeartRate: positive(number(StravaExportColumn.averageHeartRate)),
    maxHeartRate: positive(number(StravaExportColumn.maxHeartRate)),
  );
}

final _spaces = RegExp('[\\s\u00a0\u202f]');
final _number = RegExp(r'^-?\d+(\.\d+)?$');

/// A number as Strava writes it: `4551.3`, `1,000`, or `4,97` where the
/// account's language uses a decimal comma. Null when it is not a number.
double? parseStravaNumber(String raw, {required bool decimalComma}) {
  var s = raw.replaceAll(_spaces, '');
  final comma = s.lastIndexOf(',');
  final dot = s.lastIndexOf('.');
  if (comma >= 0 && dot >= 0) {
    s = comma > dot
        ? s.replaceAll('.', '').replaceFirst(',', '.')
        : s.replaceAll(',', '');
  } else if (comma >= 0) {
    s = decimalComma ? s.replaceFirst(',', '.') : s.replaceAll(',', '');
  }
  return _number.hasMatch(s) ? double.parse(s) : null;
}

/// Month names and their short forms in Strava's languages, January first.
const _monthWords = [
  'jan january januar jän janv janvier ene enero janeiro gen gennaio '
      'januari янв января',
  'feb february februar févr fév février febrero fev fevereiro febbraio '
      'februari фев февр февраля',
  'mar march mär märz mrz mars marzo março mrt maart maret мар марта',
  'apr april avr avril abr abril aprile апр апреля',
  'may mai mayo maio mag maggio mei май мая',
  'jun june juni juin junio junho giu giugno июн июня',
  'jul july juli juil juillet julio julho lug luglio июл июля',
  'aug august août agosto ago augustus agu agt agustus авг августа',
  'sep sept september septembre septiembre setiembre set setembro sett '
      'settembre сен сент сентября',
  'oct october okt oktober octobre octubre out outubro ott ottobre окт '
      'октября',
  'nov november novembre noviembre novembro ноя нояб ноября',
  'dec december dez dezember déc décembre dic diciembre dezembro dicembre '
      'des desember дек декабря',
];

final Map<String, int> _monthByWord = {
  for (var i = 0; i < _monthWords.length; i++)
    for (final word in _monthWords[i].split(' ')) word: i + 1,
};

/// Words Strava's languages put around the parts of a date, and the weekdays of
/// an HTTP-style one.
final _dateFillers =
    'de del à às a las um г pukul om mon tue wed thu fri sat sun'
        .split(' ')
        .toSet();

const _meridiemAm = {'am', '上午', '午前', '오전'};
const _meridiemPm = {'pm', '下午', '午後', '오후'};

final _dateSpaces = RegExp('[\u00a0\u202f]');
final _isoDayRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final _zoneRe =
    RegExp(r'\s*(Z|UTC|GMT|[+-]\d{2}:?\d{2})$', caseSensitive: false);
final _offsetRe = RegExp(r'^([+-])(\d{2}):?(\d{2})$');
final _clockRe = RegExp(r'\d{2}:\d{2}');
final _timeRe = RegExp(
  r'(?:^|[\s,T日일])(上午|下午|午前|午後|오전|오후)?\s*(\d{1,2})'
  r'(?::(\d{2})(?::(\d{2})(?:\.\d+)?)?|\.(\d{2})\.(\d{2}))'
  r'\s*([ap]\.?\s?m\.?)?$',
  caseSensitive: false,
);
final _yearFirstRe = RegExp(
    r'^(\d{4})\s*[-./年]\s*(\d{1,2})\s*[-./月]\s*(\d{1,2})\s*[日.]?$');
final _yearLastRe =
    RegExp(r'^(\d{1,2})\s*[-./]\s*(\d{1,2})\s*[-./]\s*(\d{4})\.?$');
final _meridiemNoise = RegExp(r'[.\s]');
final _trailingSeparators = RegExp(r'[\s,]+$');
final _dateTokens = RegExp(r'[\s,.]+');
final _year = RegExp(r'^\d{4}$');
final _dayOfMonth = RegExp(r'^\d{1,2}$');

/// The instant an "Activity Date" cell names, in UTC, or null.
///
/// Strava writes UTC clock time with no zone, so the device's own zone never
/// enters into it. Numbers split by dots or slashes are day first: only an
/// American export is month first, and that one spells the month. A date that
/// does not exist is null, not the next one that does.
DateTime? parseStravaExportDate(String? raw) {
  var s = (raw ?? '').replaceAll(_dateSpaces, ' ').trim();
  final isoDay = _isoDayRe.firstMatch(s);
  if (isoDay != null) {
    return _utc(int.parse(isoDay[1]!), int.parse(isoDay[2]!),
        int.parse(isoDay[3]!), 0, 0, 0, 0);
  }

  var offsetMin = 0;
  final zone = _zoneRe.firstMatch(s);
  if (zone != null && _clockRe.hasMatch(s.substring(0, zone.start))) {
    final m = _offsetRe.firstMatch(zone[1]!);
    if (m != null) {
      offsetMin = (m[1] == '-' ? -1 : 1) *
          (int.parse(m[2]!) * 60 + int.parse(m[3]!));
    }
    s = s.substring(0, zone.start);
  }
  final time = _timeRe.firstMatch(s);
  if (time == null) return null;
  var hour = int.parse(time[2]!);
  final meridiem = (time[1] ?? time[7] ?? '')
      .replaceAll(_meridiemNoise, '')
      .toLowerCase();
  if (meridiem.isNotEmpty && (hour < 1 || hour > 12)) return null;
  if (_meridiemPm.contains(meridiem) && hour < 12) hour += 12;
  if (_meridiemAm.contains(meridiem) && hour == 12) hour = 0;
  final minute = int.parse((time[3] ?? time[5])!);
  final second = int.parse(time[4] ?? time[6] ?? '0');

  // 日 and 일 close the date as well as opening the time.
  final opening = time[0]!;
  final closesDate = opening.startsWith('日') || opening.startsWith('일');
  final day = s.substring(0, time.start) + (closesDate ? opening[0] : '');
  final date = _readDay(day.replaceFirst(_trailingSeparators, '').trim());
  return date == null
      ? null
      : _utc(date.year, date.month, date.day, hour, minute, second, offsetMin);
}

({int year, int month, int day})? _readDay(String s) {
  final yearFirst = _yearFirstRe.firstMatch(s
      .replaceFirst('년', '年')
      .replaceFirst('월', '月')
      .replaceFirst('일', '日'));
  if (yearFirst != null) {
    return (
      year: int.parse(yearFirst[1]!),
      month: int.parse(yearFirst[2]!),
      day: int.parse(yearFirst[3]!),
    );
  }
  final yearLast = _yearLastRe.firstMatch(s);
  if (yearLast != null) {
    return (
      year: int.parse(yearLast[3]!),
      month: int.parse(yearLast[2]!),
      day: int.parse(yearLast[1]!),
    );
  }

  int? month;
  int? day;
  int? year;
  for (final token in s.toLowerCase().split(_dateTokens)) {
    if (token.isEmpty || _dateFillers.contains(token)) continue;
    if (_year.hasMatch(token) && year == null) {
      year = int.parse(token);
    } else if (_dayOfMonth.hasMatch(token) && day == null) {
      day = int.parse(token);
    } else if (_monthByWord.containsKey(token) && month == null) {
      month = _monthByWord[token];
    } else {
      return null;
    }
  }
  return year == null || month == null || day == null
      ? null
      : (year: year, month: month, day: day);
}

DateTime? _utc(int year, int month, int day, int hour, int minute, int second,
    int offsetMin) {
  if (hour > 23 || minute > 59 || second > 59) return null;
  final d = DateTime.utc(year, month, day, hour, minute, second);
  if (d.year != year || d.month != month || d.day != day) return null;
  return d.subtract(Duration(minutes: offsetMin));
}
