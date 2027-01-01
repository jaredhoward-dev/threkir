import 'dart:math' as math;
import 'dart:typed_data';

import 'package:core_models/core_models.dart';

import 'route_parser.dart' show HeartRateSample, importedElevationGain;

/// Minimal FIT file parser that extracts GPS trackpoints from activity files.
///
/// The FIT (Flexible and Interoperable Data Transfer) protocol is Garmin's
/// binary format used by Garmin, Wahoo, COROS, Hammerhead, and most cycling
/// computers. Strava data exports include FIT files for activities originally
/// recorded on these devices.
///
/// This parser reads just enough of the FIT spec to extract lat/lng/altitude/
/// timestamp/heart rate from "record" messages (global message number 20), and
/// the first "session" message's total distance. Of every other message type
/// (lap, device info, etc.) it reads only the timestamp, which is the
/// reference a later compressed-timestamp record header counts from.
class FitParser {
  /// FIT epoch: December 31, 1989, 00:00:00 UTC.
  static final _fitEpoch = DateTime.utc(1989, 12, 31);

  /// Semicircles to degrees conversion factor.
  static const _semicirclesToDegrees = 180.0 / (1 << 31);

  /// Record message global number in the FIT profile.
  static const _recordMesgNum = 20;

  /// Session message global number in the FIT profile.
  static const _sessionMesgNum = 18;
  static const _sessionFieldTotalDistance = 9;
  static const _sessionFieldSubSport = 6;

  /// FIT profile `sub_sport` values whose name says treadmill, indoor or
  /// virtual: treadmill, indoor_cycling, indoor_rowing, indoor_skiing,
  /// indoor_walking, indoor_running, virtual_activity, indoor_climbing,
  /// indoor_grinding, indoor_wheelchair_walk, indoor_wheelchair_run,
  /// indoor_hand_cycling. The web reads the same rule off the names
  /// (`parseFitBuffer` in apps/web/src/lib/integrations/garmin-fit.ts).
  static const _indoorSubSports = {1, 6, 14, 25, 27, 45, 58, 68, 71, 86, 87, 88};

  static const _fieldDescriptionMesgNum = 206;
  static const _fileCreatorMesgNum = 49;

  /// The developer field this app's FIT export names its run in, on the file
  /// creator message (decisions § 3432). Web reads the same name
  /// (`FIT_RUN_ID_FIELD` in exported_run_id.ts).
  static const runIdField = 'threkir_run_id';

  // Field definition numbers for record messages.
  static const _fieldPositionLat = 0;
  static const _fieldPositionLng = 1;
  static const _fieldAltitude = 2;
  static const _fieldHeartRate = 3;
  static const _fieldDistance = 5;
  static const _fieldTimestamp = 253;
  static const _fieldEnhancedAltitude = 78;

  /// Parse a FIT binary file into a [Route].
  ///
  /// Throws [FormatException] if the file is not a valid FIT file.
  static Route parse(Uint8List bytes) => parseWithDistances(bytes).route;

  /// [parse], plus the device's cumulative distance (FIT `record.distance`,
  /// metres) at each of the route's waypoints, index-aligned with
  /// `route.waypoints`. An entry is null where that record carried no
  /// distance; the whole list is null when none did. The distances are what
  /// the device measured (its own filtered GPS, or a foot pod / wheel), so an
  /// importer can measure embedded bests on them instead of re-estimating
  /// from the positions.
  static ({Route route, List<double?>? distancesMetres}) parseWithDistances(
      Uint8List bytes) {
    final file = parseActivity(bytes);
    return (route: file.route, distancesMetres: file.distancesMetres);
  }

  /// [parseWithDistances], plus the first session message's `total_distance`
  /// in whole metres (null when the file has no session or the session no
  /// distance) and whether its `sub_sport` says the session was on a
  /// treadmill, indoors or virtual. A treadmill file has no positions to
  /// measure, so the session total is the only distance it holds.
  /// `heartRateSeries` is the heart rate of the records that carry no usable
  /// position, in file order; those with one keep it on their waypoint. Lockstep
  /// with `parseFitBuffer` in apps/web/src/lib/integrations/garmin-fit.ts,
  /// which reads the first session the same way.
  ///
  /// `exportedRunId` is the run this app wrote the file from, or null for any
  /// other file. `hasSession` is whether the file has a session message: a
  /// watch that died before it wrote one leaves its records alone.
  static ({
    Route route,
    List<double?>? distancesMetres,
    bool hasSession,
    double? sessionDistanceMetres,
    bool indoor,
    List<HeartRateSample> heartRateSeries,
    String? exportedRunId,
  }) parseActivity(Uint8List bytes) {
    if (bytes.length < 14) {
      throw const FormatException('FIT file too short');
    }

    // -- File header --
    final headerSize = bytes[0];
    if (headerSize != 12 && headerSize != 14) {
      throw FormatException('Invalid FIT header size: $headerSize');
    }
    // Bytes 4-7: data size (little-endian)
    final dataSize = _readUint32LE(bytes, 4);
    // Bytes 8-11: ".FIT" signature
    final sig = String.fromCharCodes(bytes.sublist(8, 12));
    if (sig != '.FIT') {
      throw FormatException('Not a FIT file (signature: $sig)');
    }

    final dataStart = headerSize;
    final dataEnd = dataStart + dataSize;
    if (dataEnd > bytes.length) {
      throw const FormatException('FIT data extends past end of file');
    }

    // -- Parse data records --
    // Track definition messages so we know how to decode data messages.
    final definitions = <int, _FieldDefinition>{};
    final waypoints = <Waypoint>[];
    final distances = <double?>[];
    final heartRateSeries = <HeartRateSample>[];
    var anyDistance = false;
    _Session? session;
    int? lastTimestamp;
    _DeveloperField? runIdIn;
    String? exportedRunId;
    void addRecord(_Record rec) {
      final waypoint = rec.waypoint;
      if (waypoint == null) {
        final bpm = rec.bpm;
        if (bpm != null) {
          heartRateSeries.add((bpm: bpm, timestamp: rec.timestamp));
        }
        return;
      }
      waypoints.add(waypoint);
      distances.add(rec.distanceMetres);
      if (rec.distanceMetres != null) anyDistance = true;
    }

    var offset = dataStart;

    while (offset < dataEnd) {
      final recordHeader = bytes[offset++];
      final isCompressedTimestamp = (recordHeader & 0x80) != 0;

      if (isCompressedTimestamp) {
        // Compressed timestamp header: bits 5-6 = local message type,
        // bits 0-4 = time offset. The data body is laid out exactly as a
        // normal data message for the same local type; the only difference
        // is the timestamp comes from the header offset rather than a field.
        final localType = (recordHeader >> 5) & 0x03;
        final def = definitions[localType];
        if (def == null) {
          break; // can't decode without a definition
        }
        // The offset is the low 5 bits of the time, so it replaces those of
        // the last timestamp, 32 s later when it has wrapped below them.
        // Without a full timestamp first there is nothing to count from.
        final reference = lastTimestamp;
        if (reference != null) {
          lastTimestamp =
              reference + (((recordHeader & 0x1F) - reference) & 0x1F);
        }
        if (def.globalMesgNum == _recordMesgNum) {
          addRecord(_parseRecordMessage(bytes, offset, def,
              headerTimestamp: lastTimestamp));
        }
        offset += def.totalFieldSize;
        continue;
      }

      final isDefinition = (recordHeader & 0x40) != 0;
      final localType = recordHeader & 0x0F;

      if (isDefinition) {
        // Definition message.
        if (offset + 5 > dataEnd) break;
        offset++; // reserved byte
        final architecture = bytes[offset++]; // 0 = little-endian, 1 = big
        final bigEndian = architecture == 1;
        final globalMesgNum = bigEndian
            ? _readUint16BE(bytes, offset)
            : _readUint16LE(bytes, offset);
        offset += 2;
        final numFields = bytes[offset++];

        final fields = <_Field>[];
        var totalSize = 0;
        for (var f = 0; f < numFields; f++) {
          if (offset + 3 > dataEnd) break;
          final fieldNum = bytes[offset++];
          final size = bytes[offset++];
          final baseType = bytes[offset++];
          fields.add(_Field(fieldNum, size, baseType));
          totalSize += size;
        }

        // Handle developer fields (bit 5 of record header).
        final developerFields = <_DeveloperField>[];
        if ((recordHeader & 0x20) != 0) {
          if (offset < dataEnd) {
            final numDevFields = bytes[offset++];
            for (var d = 0; d < numDevFields; d++) {
              if (offset + 3 > dataEnd) break;
              final fieldNum = bytes[offset++];
              final size = bytes[offset++];
              final dataIndex = bytes[offset++];
              developerFields.add((
                dataIndex: dataIndex,
                fieldNum: fieldNum,
                start: totalSize,
                size: size,
              ));
              totalSize += size;
            }
          }
        }

        definitions[localType] = _FieldDefinition(
          globalMesgNum: globalMesgNum,
          bigEndian: bigEndian,
          fields: fields,
          developerFields: developerFields,
          totalFieldSize: totalSize,
        );
      } else {
        // Data message.
        final def = definitions[localType];
        if (def == null) {
          break;
        }

        lastTimestamp = _readTimestamp(bytes, offset, def) ?? lastTimestamp;
        if (def.globalMesgNum == _recordMesgNum) {
          addRecord(_parseRecordMessage(bytes, offset, def));
        } else if (def.globalMesgNum == _sessionMesgNum) {
          session ??= _parseSessionMessage(bytes, offset, def);
        } else if (def.globalMesgNum == _fieldDescriptionMesgNum) {
          runIdIn ??= _runIdFieldIn(bytes, offset, def);
        } else if (def.globalMesgNum == _fileCreatorMesgNum) {
          for (final field in def.developerFields) {
            if (field.dataIndex == runIdIn?.dataIndex &&
                field.fieldNum == runIdIn?.fieldNum) {
              exportedRunId ??=
                  _runId(_readString(bytes, offset + field.start, field.size));
            }
          }
        }
        offset += def.totalFieldSize;
      }
    }

    return (
      route: _buildRoute(waypoints),
      distancesMetres: anyDistance ? distances : null,
      hasSession: session != null,
      sessionDistanceMetres: session?.distanceMetres,
      indoor: _indoorSubSports.contains(session?.subSport),
      heartRateSeries: heartRateSeries,
      exportedRunId: exportedRunId,
    );
  }

  /// The developer field a field description message describes, when it is
  /// [runIdField].
  static _DeveloperField? _runIdFieldIn(
      Uint8List bytes, int startOffset, _FieldDefinition def) {
    int? dataIndex;
    int? fieldNum;
    String? name;
    var offset = startOffset;
    for (final field in def.fields) {
      if (offset + field.size > bytes.length) break;
      switch (field.fieldNum) {
        case 0:
          dataIndex = bytes[offset];
        case 1:
          fieldNum = bytes[offset];
        case 3:
          name = _readString(bytes, offset, field.size);
      }
      offset += field.size;
    }
    return dataIndex != null && fieldNum != null && name == runIdField
        ? (dataIndex: dataIndex, fieldNum: fieldNum, start: 0, size: 0)
        : null;
  }

  static String _readString(Uint8List bytes, int start, int size) =>
      start + size > bytes.length
          ? ''
          : String.fromCharCodes(
              bytes.sublist(start, start + size).takeWhile((b) => b != 0));

  static final _uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

  static String? _runId(String value) {
    final id = value.trim().toLowerCase();
    return _uuid.hasMatch(id) ? id : null;
  }

  static _Session _parseSessionMessage(
      Uint8List bytes, int startOffset, _FieldDefinition def) {
    double? distanceMetres;
    int? subSport;
    var offset = startOffset;
    for (final field in def.fields) {
      if (offset + field.size > bytes.length) break;
      if (field.fieldNum == _sessionFieldSubSport && field.size >= 1) {
        subSport = bytes[offset];
      } else if (field.fieldNum == _sessionFieldTotalDistance &&
          field.size >= 4) {
        final v = def.bigEndian
            ? _readUint32BE(bytes, offset)
            : _readUint32LE(bytes, offset);
        if (v != 0xFFFFFFFF) distanceMetres = (v / 100.0).roundToDouble();
      }
      offset += field.size;
    }
    return _Session(distanceMetres, subSport);
  }

  /// The message's timestamp (field 253, the same number in every message
  /// type) in FIT seconds, or null when it has none.
  static int? _readTimestamp(
      Uint8List bytes, int startOffset, _FieldDefinition def) {
    var offset = startOffset;
    for (final field in def.fields) {
      if (offset + field.size > bytes.length) break;
      if (field.fieldNum == _fieldTimestamp && field.size >= 4) {
        final v = def.bigEndian
            ? _readUint32BE(bytes, offset)
            : _readUint32LE(bytes, offset);
        return v == 0xFFFFFFFF ? null : v;
      }
      offset += field.size;
    }
    return null;
  }

  /// [headerTimestamp] is the time a compressed-timestamp header gave the
  /// message, in FIT seconds; it is the message's time when set.
  static _Record _parseRecordMessage(
      Uint8List bytes, int startOffset, _FieldDefinition def,
      {int? headerTimestamp}) {
    int? rawDistance;
    int? rawLat;
    int? rawLng;
    int? rawAltitude;
    int? rawEnhancedAlt;
    int? rawTimestamp = headerTimestamp;
    int? bpm;

    var offset = startOffset;
    for (final field in def.fields) {
      if (offset + field.size > bytes.length) break;

      switch (field.fieldNum) {
        case _fieldPositionLat:
          if (field.size >= 4) {
            rawLat = def.bigEndian
                ? _readSint32BE(bytes, offset)
                : _readSint32LE(bytes, offset);
            if (rawLat == 0x7FFFFFFF) rawLat = null; // invalid sentinel
          }
        case _fieldPositionLng:
          if (field.size >= 4) {
            rawLng = def.bigEndian
                ? _readSint32BE(bytes, offset)
                : _readSint32LE(bytes, offset);
            if (rawLng == 0x7FFFFFFF) rawLng = null;
          }
        case _fieldAltitude:
          if (field.size >= 2) {
            final v = def.bigEndian
                ? _readUint16BE(bytes, offset)
                : _readUint16LE(bytes, offset);
            if (v != 0xFFFF) rawAltitude = v;
          }
        case _fieldEnhancedAltitude:
          if (field.size >= 4) {
            final v = def.bigEndian
                ? _readUint32BE(bytes, offset)
                : _readUint32LE(bytes, offset);
            if (v != 0xFFFFFFFF) rawEnhancedAlt = v;
          }
        case _fieldHeartRate:
          // 0xFF is FIT's "no reading", and falls outside the bounds.
          final v = bytes[offset];
          if (v >= 30 && v <= 230) bpm = v;
        case _fieldDistance:
          if (field.size >= 4) {
            final v = def.bigEndian
                ? _readUint32BE(bytes, offset)
                : _readUint32LE(bytes, offset);
            if (v != 0xFFFFFFFF) rawDistance = v;
          }
        case _fieldTimestamp:
          if (field.size >= 4) {
            final v = def.bigEndian
                ? _readUint32BE(bytes, offset)
                : _readUint32LE(bytes, offset);
            if (v != 0xFFFFFFFF) rawTimestamp = headerTimestamp ?? v;
          }
      }
      offset += field.size;
    }

    final timestamp = rawTimestamp == null
        ? null
        : _fitEpoch.add(Duration(seconds: rawTimestamp));
    final withoutPosition = _Record(null, null, bpm, timestamp);
    if (rawLat == null || rawLng == null) return withoutPosition;

    final lat = rawLat * _semicirclesToDegrees;
    final lng = rawLng * _semicirclesToDegrees;
    // Semicircles cover the whole signed 32-bit range, so the conversion maps
    // a garbage word onto a perfectly finite degree value anywhere in
    // [-180, 180) — a byte offset off by one, or a field the definition
    // mislabelled as position, decodes as a latitude of 178 rather than as
    // anything a bounds check on the raw integer would catch. Latitude past
    // ±90 is not a place, so refuse the point, exactly as the XML parsers do.
    if (lat.abs() > 90 || lng.abs() > 180) return withoutPosition;

    double? elevation;
    if (rawEnhancedAlt != null) {
      elevation = rawEnhancedAlt / 5.0 - 500.0;
    } else if (rawAltitude != null) {
      elevation = rawAltitude / 5.0 - 500.0;
    }

    return _Record(
      Waypoint(
        lat: lat,
        lng: lng,
        elevationMetres: elevation,
        timestamp: timestamp,
        bpm: bpm,
      ),
      rawDistance == null ? null : rawDistance / 100.0,
      bpm,
      timestamp,
    );
  }

  static Route _buildRoute(List<Waypoint> points) {
    double distance = 0;
    for (int i = 1; i < points.length; i++) {
      distance += _haversine(
        points[i - 1].lat,
        points[i - 1].lng,
        points[i].lat,
        points[i].lng,
      );
    }
    return Route(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: 'FIT activity',
      waypoints: points,
      distanceMetres: distance,
      elevationGainMetres: importedElevationGain(points),
    );
  }

  // -- Binary readers --

  static int _readUint16LE(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
  static int _readUint16BE(Uint8List b, int o) => (b[o] << 8) | b[o + 1];
  static int _readUint32LE(Uint8List b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
  static int _readUint32BE(Uint8List b, int o) =>
      (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  static int _readSint32LE(Uint8List b, int o) {
    final v = _readUint32LE(b, o);
    return v >= 0x80000000 ? v - 0x100000000 : v;
  }

  static int _readSint32BE(Uint8List b, int o) {
    final v = _readUint32BE(b, o);
    return v >= 0x80000000 ? v - 0x100000000 : v;
  }

  static double _haversine(
      double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLng = (lng2 - lng1) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(a));
  }
}

/// `start` counts from the first byte of the message.
typedef _DeveloperField = ({int dataIndex, int fieldNum, int start, int size});

class _FieldDefinition {
  final int globalMesgNum;
  final bool bigEndian;
  final List<_Field> fields;
  final List<_DeveloperField> developerFields;
  final int totalFieldSize;

  const _FieldDefinition({
    required this.globalMesgNum,
    required this.bigEndian,
    required this.fields,
    required this.developerFields,
    required this.totalFieldSize,
  });
}

class _Field {
  final int fieldNum;
  final int size;
  final int baseType;

  const _Field(this.fieldNum, this.size, this.baseType);
}

class _Record {
  /// Null when the record has no usable position.
  final Waypoint? waypoint;
  final double? distanceMetres;
  final int? bpm;
  final DateTime? timestamp;
  const _Record(this.waypoint, this.distanceMetres, this.bpm, this.timestamp);
}

class _Session {
  final double? distanceMetres;
  final int? subSport;
  const _Session(this.distanceMetres, this.subSport);
}
